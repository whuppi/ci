#!/usr/bin/env bash
# Installs the pinned Firefox and geckodriver, then writes the policy file.
#
# The firefox capability's logic: action.yml only runs this script and then
# writes its two fixed literals to GITHUB_ENV and GITHUB_PATH. Run it on a
# Linux, macOS or Windows (Git bash) runner, chosen by RUNNER_OS. It reads the
# pins from tool/versions.env and downloads through tool/fetch_verified.sh,
# both found from this file's own location. Firefox and geckodriver go to
# folders of their own, never over the runner image's Firefox.
#
# The policy file sets the two preferences that answer
# `navigator.storage.persist()`'s prompt (dom.storageManager.prompt.testing and
# .allow) in the pinned Firefox's own `distribution` folder.
#
# Result: when INSTALL_RESULT names a file, it gets two lines at the end,
#   executable=<path of the Firefox program>
#   driver-dir=<folder that holds geckodriver>
# The script never writes GITHUB_ENV or GITHUB_PATH.
#
# Seams for the offline test (install_test.sh); each default is what a runner
# uses, so nothing changes when they are unset:
#   FIREFOX_OPT_DIR       Linux: folder of firefox-pinned and geckodriver-pinned;
#                         macOS: folder of geckodriver-pinned (default /opt)
#   FIREFOX_MAC_APP       the macOS app folder (default "/Applications/Firefox Pinned.app")
#   FIREFOX_WIN_DRIVER_DIR  Windows geckodriver folder (default /c/geckodriver-pinned)
#   FIREFOX_AS_ROOT       the command that runs a write as root on Linux and
#                         macOS; set and empty runs it as the caller (default sudo)
#   FIREFOX_FETCH         the download script (default tool/fetch_verified.sh)
#   FIREFOX_LOCK_DIR      folder of the macOS install lock (default /tmp)
#   FIREFOX_TMP           folder of the Linux and macOS work folder (default
#                         TMPDIR, else /tmp); Windows uses RUNNER_TEMP
#
# Usage: RUNNER_OS=<Linux|macOS|Windows> install.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
CI_ROOT="$here/../../.."
source "$CI_ROOT/tool/versions.env"

opt_dir="${FIREFOX_OPT_DIR:-/opt}"
mac_app="${FIREFOX_MAC_APP:-/Applications/Firefox Pinned.app}"
win_driver_dir="${FIREFOX_WIN_DRIVER_DIR:-/c/geckodriver-pinned}"
as_root="${FIREFOX_AS_ROOT-sudo}"
fetch="${FIREFOX_FETCH:-$CI_ROOT/tool/fetch_verified.sh}"
lock_dir="${FIREFOX_LOCK_DIR:-/tmp}"
tmp_dir="${FIREFOX_TMP:-${TMPDIR:-/tmp}}"

install_linux() {
  echo "Firefox: $FIREFOX_VERSION (pinned, verified)"
  work=$(mktemp -d "$tmp_dir/firefox.XXXXXX")
  bash "$fetch" "https://archive.mozilla.org/pub/firefox/releases/$FIREFOX_VERSION/linux-x86_64/en-US/firefox-$FIREFOX_VERSION.tar.xz" "$FIREFOX_SHA256_LINUX_X64" "$work/firefox.tar.xz"
  $as_root rm -rf "$opt_dir/firefox-pinned"
  $as_root mkdir -p "$opt_dir/firefox-pinned"
  $as_root tar -xJf "$work/firefox.tar.xz" -C "$opt_dir/firefox-pinned"
  bash "$fetch" "https://github.com/mozilla/geckodriver/releases/download/v$GECKODRIVER_VERSION/geckodriver-v$GECKODRIVER_VERSION-linux64.tar.gz" "$GECKODRIVER_SHA256_LINUX_X64" "$work/geckodriver.tar.gz"
  $as_root rm -rf "$opt_dir/geckodriver-pinned"
  $as_root mkdir -p "$opt_dir/geckodriver-pinned"
  $as_root tar -xzf "$work/geckodriver.tar.gz" -C "$opt_dir/geckodriver-pinned"
  $as_root chmod +x "$opt_dir/geckodriver-pinned/geckodriver"
  rm -rf "${work:?}"
}

# Runs in a subshell, so its lock is released when the install ends and the
# policy step that follows runs outside it.
install_macos() {
  local app="$mac_app"
  local bin="$app/Contents/MacOS/firefox"
  local driver_dir="$opt_dir/geckodriver-pinned"
  echo "Firefox: $FIREFOX_VERSION (pinned, verified)"
  # Jobs can share one machine (several runners in one VM): only one
  # installs at a time, and one that finds the pinned build in place
  # leaves it alone, since another job may be running it.
  # Plain variables, not local ones: the exit trap reads them after this
  # function has returned.
  lock="$lock_dir/whuppi-firefox-install.lock"
  mnt=""
  cleanup() {
    if [ -n "$mnt" ]; then hdiutil detach "$mnt" -force >/dev/null 2>&1 || true; fi
    rmdir "$lock" 2>/dev/null || true
  }
  local waited=0
  until mkdir "$lock" 2>/dev/null; do
    if [ "$waited" -ge 600 ]; then echo "another Firefox install held $lock for 10 minutes" >&2; exit 1; fi
    sleep 2; waited=$((waited + 2))
  done
  trap cleanup EXIT
  local have_firefox have_driver
  have_firefox=$("$bin" --version 2>/dev/null || true)
  have_driver=$("$driver_dir/geckodriver" --version 2>/dev/null || true)
  if [ "$have_firefox" = "Mozilla Firefox $FIREFOX_VERSION" ] \
     && [ "${have_driver#geckodriver $GECKODRIVER_VERSION }" != "$have_driver" ]; then
    echo "already installed"
  else
    work=$(mktemp -d "$tmp_dir/firefox.XXXXXX")
    bash "$fetch" "https://archive.mozilla.org/pub/firefox/releases/$FIREFOX_VERSION/mac/en-US/Firefox%20$FIREFOX_VERSION.dmg" "$FIREFOX_SHA256_MACOS" "$work/firefox.dmg"
    mnt="$work/mnt"
    mkdir -p "$mnt"
    hdiutil attach -nobrowse -readonly -noverify -mountpoint "$mnt" "$work/firefox.dmg" >/dev/null
    $as_root rm -rf "$app"
    $as_root cp -R "$mnt/Firefox.app" "$app"
    hdiutil detach "$mnt" >/dev/null
    mnt=""
    bash "$fetch" "https://github.com/mozilla/geckodriver/releases/download/v$GECKODRIVER_VERSION/geckodriver-v$GECKODRIVER_VERSION-macos-aarch64.tar.gz" "$GECKODRIVER_SHA256_MACOS_ARM64" "$work/geckodriver.tar.gz"
    $as_root rm -rf "$driver_dir"
    $as_root mkdir -p "$driver_dir"
    $as_root tar -xzf "$work/geckodriver.tar.gz" -C "$driver_dir"
    $as_root chmod +x "$driver_dir/geckodriver"
    rm -rf "${work:?}"
  fi
}

install_windows() {
  echo "Firefox: $FIREFOX_VERSION (pinned, verified)"
  bash "$fetch" "https://archive.mozilla.org/pub/firefox/releases/$FIREFOX_VERSION/win64/en-US/Firefox%20Setup%20$FIREFOX_VERSION.exe" "$FIREFOX_SHA256_WINDOWS_X64" "$RUNNER_TEMP/firefox-setup.exe"
  # The full installer's silent switches are documented at
  # https://firefox-source-docs.mozilla.org/browser/installer/windows/installer/FullConfig.html :
  # /S installs without a window, /InstallDirectoryPath is the whole
  # install location, /MaintenanceService=false skips the update service.
  # Git bash rewrites an argument that starts with a slash into a Windows
  # path, so /S would reach the installer as a folder name and it would
  # install nothing. The two variables switch that rewriting off for this
  # one command.
  MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' "$RUNNER_TEMP/firefox-setup.exe" /S "/InstallDirectoryPath=$(cygpath -w "$install_dir")" /MaintenanceService=false
  rm "$RUNNER_TEMP/firefox-setup.exe"
  if [ ! -f "$install_dir/firefox.exe" ]; then echo "::error::the Firefox installer left no firefox.exe in $install_dir"; exit 1; fi
  bash "$fetch" "https://github.com/mozilla/geckodriver/releases/download/v$GECKODRIVER_VERSION/geckodriver-v$GECKODRIVER_VERSION-win64.zip" "$GECKODRIVER_SHA256_WINDOWS_X64" "$RUNNER_TEMP/geckodriver.zip"
  mkdir -p "$win_driver_dir"
  bash "$CI_ROOT/tool/ci/unpack_zip.sh" "$RUNNER_TEMP/geckodriver.zip" "$win_driver_dir" && rm "$RUNNER_TEMP/geckodriver.zip"
}

case "$RUNNER_OS" in
  Linux)
    executable="$opt_dir/firefox-pinned/firefox/firefox"
    driver_dir="$opt_dir/geckodriver-pinned"
    policy_dir="$(dirname "$executable")/distribution"
    install_linux ;;
  macOS)
    executable="$mac_app/Contents/MacOS/firefox"
    driver_dir="$opt_dir/geckodriver-pinned"
    policy_dir="$(dirname "$executable")/../Resources/distribution"
    ( install_macos ) ;;
  Windows)
    install_dir="$RUNNER_TEMP/firefox-pinned"
    executable="$install_dir/firefox.exe"
    driver_dir="$win_driver_dir"
    policy_dir="$(dirname "$executable")/distribution"
    as_root=""
    install_windows ;;
  *)
    echo "::error::Unsupported OS: $RUNNER_OS"; exit 1 ;;
esac

policy='{"policies":{"Preferences":{"dom.storageManager.prompt.testing":{"Value":true,"Status":"locked"},"dom.storageManager.prompt.testing.allow":{"Value":true,"Status":"locked"}}}}'
$as_root mkdir -p "$policy_dir"
echo "$policy" | $as_root tee "$policy_dir/policies.json" >/dev/null
echo "Firefox policy: $policy_dir/policies.json"
case "$RUNNER_OS" in
  Windows) "$executable" --version | cat ;;
  *)       "$executable" --version ;;
esac
# The pinned folder leads the path in a job, so this finds the pinned driver.
gecko=$(PATH="$driver_dir:$PATH" command -v geckodriver)
gecko_version=$("$gecko" --version)
echo "geckodriver: $gecko: ${gecko_version%%$'\n'*}"

if [ -n "${INSTALL_RESULT:-}" ]; then
  {
    echo "executable=$executable"
    echo "driver-dir=$driver_dir"
  } > "$INSTALL_RESULT"
fi
