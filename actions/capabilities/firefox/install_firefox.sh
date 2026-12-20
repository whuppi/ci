#!/usr/bin/env bash
# Installs the pinned Firefox and geckodriver, then writes the policy file.
#
# The firefox capability's logic: action.yml only runs this script and then
# writes its two fixed literals to GITHUB_ENV and GITHUB_PATH; the script
# itself adds MOZ_ASSUME_USER_NS=0 to GITHUB_ENV on Linux for Firefox before
# 124. Run it on a Linux, macOS or Windows (Git bash) runner, chosen by
# RUNNER_OS. It reads the
# pins from tool/versions.env and downloads through tool/fetch_verified.sh,
# both found from this file's own location; the download addresses come from
# tool/ci/browser_urls.sh, which the shared pins job asks too. Firefox and geckodriver go to
# folders of their own, never over the runner image's Firefox.
#
# The policy file sets the two preferences that answer
# `navigator.storage.persist()`'s prompt (dom.storageManager.prompt.testing and
# .allow) in the pinned Firefox's own `distribution` folder.
#
# INPUTS_FLOOR names the floor a package supports, a major version such as
# 126; empty (the default) installs the pinned build. A floor reads the exact
# build and its hashes from the caller's own tool/versions.env in the working
# folder, through load_pins of this repository's tool/pins.sh (a variable of
# the environment wins):
#   FIREFOX_FLOOR_VERSION                 a full version, such as 126.0
#   FIREFOX_FLOOR_SHA256_<PLATFORM>       the Firefox archive
#   GECKODRIVER_FLOOR_VERSION             optional: a geckodriver of the floor
#   GECKODRIVER_FLOOR_SHA256_<PLATFORM>   its archive (needed with the version)
# <PLATFORM> is LINUX_X64, MACOS or WINDOWS_X64 for Firefox, and LINUX_X64,
# MACOS_ARM64 or WINDOWS_X64 for geckodriver, as in the pinned keys. Without
# GECKODRIVER_FLOOR_VERSION the pinned geckodriver is installed. A floor is
# refused, before any download, when the Firefox version is missing, is not
# "<floor>" and does not begin with "<floor>.", or when a hash this platform
# needs is missing.
#
# Result: when RESULT_FILE names a file, it gets two lines at the end,
#   executable=<path of the Firefox program>
#   driver-dir=<folder that holds geckodriver>
# On Linux a Firefox whose major is below 124 also appends the fixed line
# MOZ_ASSUME_USER_NS=0 to GITHUB_ENV (when set), the workaround for Ubuntu
# 24.04's AppArmor user-namespace restriction (see the comment at the end).
# The script never writes GITHUB_PATH.
#
# INPUTS_PINS_FILE is the caller's pin file for a floor (the action's `pins-file`
# input; default tool/versions.env in the working folder, also when empty).
#
# Overrides for the offline test (install_firefox_test.sh); each default is what a runner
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
#   FIREFOX_LDD           the ldd program that reads libxul.so's needs on Linux
#                         (default ldd)
#   FIREFOX_APT_INSTALL   the apt helper that installs a missing library's
#                         package on Linux (default tool/ci/apt_install.sh)
#
# Usage: RUNNER_OS=<Linux|macOS|Windows> [INPUTS_FLOOR=<major>] install_firefox.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"
CI_ROOT="$(ci_root)"
source "$CI_ROOT/tool/versions.env"
source "$CI_ROOT/tool/pins.sh"
source "$CI_ROOT/tool/ci/browser_urls.sh"

opt_dir="${FIREFOX_OPT_DIR:-/opt}"
mac_app="${FIREFOX_MAC_APP:-/Applications/Firefox Pinned.app}"
win_driver_dir="${FIREFOX_WIN_DRIVER_DIR:-/c/geckodriver-pinned}"
as_root="$(as_root FIREFOX)"
fetch="${FIREFOX_FETCH:-$CI_ROOT/tool/fetch_verified.sh}"
ldd="${FIREFOX_LDD:-ldd}"
apt_install="${FIREFOX_APT_INSTALL:-$CI_ROOT/tool/ci/apt_install.sh}"
lock_dir="${FIREFOX_LOCK_DIR:-/tmp}"
tmp_dir="${FIREFOX_TMP:-${TMPDIR:-/tmp}}"
floor="${INPUTS_FLOOR:-}"

# The key suffixes of this system's hashes; an unsupported system is refused
# below, with the others.
case "$RUNNER_OS" in
  Linux)   ff_key=LINUX_X64;   gd_key=LINUX_X64 ;;
  macOS)   ff_key=MACOS;       gd_key=MACOS_ARM64 ;;
  Windows) ff_key=WINDOWS_X64; gd_key=WINDOWS_X64 ;;
  *)       ff_key="";          gd_key="" ;;
esac

# The builds to install: the pinned ones, or the caller's floor.
ff_version="$FIREFOX_VERSION"
gd_version="$GECKODRIVER_VERSION"
ff_var="FIREFOX_SHA256_$ff_key"
gd_var="GECKODRIVER_SHA256_$gd_key"
if [ -n "$floor" ] && [ -n "$ff_key" ]; then
  load_pins "${INPUTS_PINS_FILE:-$PWD/tool/versions.env}"
  ff_version="${FIREFOX_FLOOR_VERSION:-}"
  case "$ff_version" in
    "$floor"|"$floor".*) ;;
    *) echo "::error::firefox: the row asks for floor $floor, tool/versions.env pins FIREFOX_FLOOR_VERSION=$ff_version" >&2; exit 1 ;;
  esac
  ff_var="FIREFOX_FLOOR_SHA256_$ff_key"
  need="$ff_var"
  if [ -n "${GECKODRIVER_FLOOR_VERSION:-}" ]; then
    gd_version="$GECKODRIVER_FLOOR_VERSION"
    gd_var="GECKODRIVER_FLOOR_SHA256_$gd_key"
    need="$need $gd_var"
  fi
  for var in $need; do
    if [ -z "${!var:-}" ]; then
      echo "::error::firefox: the row asks for floor $floor, tool/versions.env pins no $var" >&2
      exit 1
    fi
  done
fi
ff_sha="${!ff_var:-}"
gd_sha="${!gd_var:-}"

# Missing shared library -> Ubuntu package that provides it. One pair per line.
# Firefox 119 and older link dbus-glib; Firefox 120 switched to GDBus (Mozilla
# bug 1532281), so a newer build lists the library and nothing is installed.
library_packages='
libdbus-glib-1.so.2 libdbus-glib-1-2
'

package_for_library() {
  local lib="$1" package
  package="$(awk -v lib="$lib" '$1 == lib { print $2; found = 1 } END { exit !found }' <<< "$library_packages")" || return 1
  printf '%s' "$package"
}

install_missing_libraries() {
  local libxul="$1" lib ldd_out package
  # Firefox loads its own libraries from its folder (its launcher puts the
  # folder on the library path), so ldd reads libxul.so with that folder on
  # the path: only a library of the system can be missing.
  ldd_out="$(LD_LIBRARY_PATH="$(dirname "$libxul")${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" "$ldd" "$libxul" 2>&1 || true)"
  while IFS= read -r lib; do
    [ -n "$lib" ] || continue
    if ! package="$(package_for_library "$lib")"; then
      echo "::error::firefox: $lib is not found and no package is known to provide it" >&2
      exit 1
    fi
    echo "Firefox needs $lib: installing $package"
    bash "$apt_install" "$package"
  done < <(printf '%s\n' "$ldd_out" | awk '$2 == "=>" && $3 == "not" && $4 == "found" { print $1 }' | sort -u)
}

install_linux() {
  echo "Firefox: $ff_version (pinned, verified)"
  work=$(mktemp -d "$tmp_dir/firefox.XXXXXX")
  # .tar.xz or .tar.bz2 by the version (tool/ci/browser_urls.sh); tar -xf
  # detects the compression.
  url="$(firefox_url "$ff_version" "$ff_key")"
  archive="$work/firefox.tar.${url##*.tar.}"
  bash "$fetch" "$url" "$ff_sha" "$archive"
  $as_root rm -rf "$opt_dir/firefox-pinned"
  $as_root mkdir -p "$opt_dir/firefox-pinned"
  $as_root tar -xf "$archive" -C "$opt_dir/firefox-pinned"
  install_missing_libraries "$opt_dir/firefox-pinned/firefox/libxul.so"
  bash "$fetch" "$(geckodriver_url "$gd_version" "$gd_key")" "$gd_sha" "$work/geckodriver.tar.gz"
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
  echo "Firefox: $ff_version (pinned, verified)"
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
  if [ "$have_firefox" = "Mozilla Firefox $ff_version" ] \
     && [ "${have_driver#geckodriver $gd_version }" != "$have_driver" ]; then
    echo "already installed"
  else
    work=$(mktemp -d "$tmp_dir/firefox.XXXXXX")
    bash "$fetch" "$(firefox_url "$ff_version" "$ff_key")" "$ff_sha" "$work/firefox.dmg"
    mnt="$work/mnt"
    mkdir -p "$mnt"
    hdiutil attach -nobrowse -readonly -noverify -mountpoint "$mnt" "$work/firefox.dmg" >/dev/null
    $as_root rm -rf "$app"
    $as_root cp -R "$mnt/Firefox.app" "$app"
    hdiutil detach "$mnt" >/dev/null
    mnt=""
    bash "$fetch" "$(geckodriver_url "$gd_version" "$gd_key")" "$gd_sha" "$work/geckodriver.tar.gz"
    $as_root rm -rf "$driver_dir"
    $as_root mkdir -p "$driver_dir"
    $as_root tar -xzf "$work/geckodriver.tar.gz" -C "$driver_dir"
    $as_root chmod +x "$driver_dir/geckodriver"
    rm -rf "${work:?}"
  fi
}

install_windows() {
  echo "Firefox: $ff_version (pinned, verified)"
  bash "$fetch" "$(firefox_url "$ff_version" "$ff_key")" "$ff_sha" "$RUNNER_TEMP/firefox-setup.exe"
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
  if [ ! -f "$install_dir/firefox.exe" ]; then echo "::error::firefox: the Firefox installer left no firefox.exe in $install_dir" >&2; exit 1; fi
  bash "$fetch" "$(geckodriver_url "$gd_version" "$gd_key")" "$gd_sha" "$RUNNER_TEMP/geckodriver.zip"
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
    echo "::error::firefox: Unsupported OS: $RUNNER_OS" >&2; exit 1 ;;
esac

# The build never updates itself: a pinned or a floor Firefox that replaced
# itself during a run would be another browser than the row names.
policy='{"policies":{"DisableAppUpdate":true,"Preferences":{"dom.storageManager.prompt.testing":{"Value":true,"Status":"locked"},"dom.storageManager.prompt.testing.allow":{"Value":true,"Status":"locked"}}}}'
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

write_result executable "$executable"
write_result driver-dir "$driver_dir"

# Ubuntu 24.04's AppArmor unprivileged-userns restriction crashes Firefox
# before 124: its combined clone(NEWUSER | NEWPID) succeeds while later
# capability use is blocked (Mozilla bug 1884347); the fix was verified in
# 124 and ESR 115.10, and ci pins no ESR, so a plain major check is enough.
# Read the version from the pin, never from the user agent.
# MOZ_ASSUME_USER_NS=0 skips that sandbox path and leaves the content sandbox
# on.
ff_major="${ff_version%%.*}"
if [ "$RUNNER_OS" = Linux ] && [ -n "${GITHUB_ENV:-}" ] && [ "$ff_major" -lt 124 ]; then
  printf 'MOZ_ASSUME_USER_NS=0\n' >> "$GITHUB_ENV"
fi
