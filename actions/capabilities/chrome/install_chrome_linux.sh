# shellcheck shell=bash
# The install of Chrome on Linux, and the AppArmor profile its sandbox needs there, which
# install_chrome.sh sources. It takes root, as_root, fetch, CI_ROOT, install_dir, version,
# platform, position, chrome_sha and driver_sha from the caller, and sets starter.

# allow_sandbox <program>: Ubuntu 23.10 and later let a program make a user
# namespace only when an AppArmor profile says so, and Chrome's sandbox needs one:
# without it Chrome ends at its start with "No usable sandbox!". Ubuntu's own profile
# names Google's path alone, so ours names the installed program, as Chromium's
# documentation gives it (docs/security/apparmor-userns-restrictions.md). It allows
# that one program and switches nothing off; no profile is written where the kernel has
# no such restriction (an older system's parser does not know these words either).
allow_sandbox() {
  : "${root?}" "${as_root?}"  # the caller's, either may be empty
  [ -e "$root/proc/sys/kernel/apparmor_restrict_unprivileged_userns" ] || return 0  # passes: this kernel restricts no user namespaces
  local profile="$root/etc/apparmor.d/whuppi-chrome-for-testing"
  $as_root mkdir -p "$root/etc/apparmor.d"
  printf '%s\n' \
    '# Written by whuppi/ci (actions/capabilities/chrome/install_chrome.sh).' \
    'abi <abi/4.0>,' \
    'include <tunables/global>' \
    "profile whuppi-chrome-for-testing \"$1\" flags=(unconfined) {" \
    '  userns,' \
    '  include if exists <local/whuppi-chrome-for-testing>' \
    '}' | $as_root tee "$profile" > /dev/null
  $as_root apparmor_parser -r "$profile" || { echo "::error::chrome: the AppArmor profile of $1 could not be loaded" >&2; exit 1; }
  echo "chrome: AppArmor lets $1 make the namespaces of its sandbox"
}

# Sets starter to what the links and the result name: the Chrome binary, or,
# for a snapshot build below 112, the launcher that opens a debugging port.
install_linux() {
  # The caller's: root, as_root and position may be empty, the rest may not.
  : "${root?}" "${as_root?}" "${position?}" "${fetch:?}" "${CI_ROOT:?}" "${install_dir:?}" "${version:?}" \
    "${platform:?}" "${chrome_sha:?}" "${driver_sha:?}"
  local chrome_dir=chrome-linux64 driver_folder=chromedriver-linux64 chrome_bin driver_bin
  if [ -n "$position" ]; then
    chrome_dir=chrome-linux
    driver_folder=chromedriver_linux64
    echo "Chromium snapshot $position: $version (pinned, verified)"
  else
    echo "Chrome for Testing: $version (pinned, verified)"
  fi
  chrome_bin="$install_dir/$chrome_dir/chrome"
  driver_bin="$install_dir/$driver_folder/chromedriver"
  starter="$chrome_bin"
  $as_root mkdir -p "$install_dir"
  bash "$fetch" "$(chrome_url "$version" "$platform" chrome "$position")" "$chrome_sha" "$root/tmp/chrome.zip"
  $as_root bash "$CI_ROOT/tool/ci/unpack_zip.sh" "$root/tmp/chrome.zip" "$install_dir" && rm "$root/tmp/chrome.zip"
  bash "$fetch" "$(chrome_url "$version" "$platform" driver "$position")" "$driver_sha" "$root/tmp/chromedriver.zip"
  $as_root bash "$CI_ROOT/tool/ci/unpack_zip.sh" "$root/tmp/chromedriver.zip" "$install_dir" && rm "$root/tmp/chromedriver.zip"
  $as_root chmod +x "$chrome_bin" "$driver_bin"
  allow_sandbox "$chrome_bin"
  if [ -n "$position" ] && [ "${version%%.*}" -lt 112 ]; then
    starter="$install_dir/chrome-floor-launcher"
    printf '%s\n' '#!/bin/sh' \
      '# A Chrome older than 112 has only the old headless mode, which exits when' \
      '# the page has loaded unless a debugging port is open. A test program that' \
      '# starts Chrome headless would lose it at once, so the port is opened here.' \
      "exec \"$chrome_bin\" --remote-debugging-port=0 \"\$@\"" | $as_root tee "$starter" >/dev/null
    $as_root chmod 755 "$starter"
  fi
  $as_root apt-get remove -y google-chrome-stable 2>/dev/null || true
  $as_root dpkg --purge google-chrome-stable 2>/dev/null || true
  $as_root ln -sf "$starter" "$root/usr/bin/google-chrome-stable"
  $as_root ln -sf "$starter" "$root/usr/bin/google-chrome"
  $as_root mkdir -p "$root/opt/google/chrome"
  $as_root ln -sf "$starter" "$root/opt/google/chrome/chrome"
  $as_root ln -sf "$driver_bin" "$root/usr/local/bin/chromedriver"
}
