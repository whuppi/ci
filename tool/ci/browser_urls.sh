# shellcheck shell=bash
# The download addresses of the browsers and drivers the capabilities install,
# in one place: the chrome and firefox capabilities build their addresses
# here, and tool/ci/shared_pins.sh asks the same addresses in `floors`, so the
# build that is downloaded and the build that is watched can never differ.
#
# Source it, never run it. Each function prints one address, or returns 1 for
# a platform it does not know. <platform> is the suffix of the pinned hash
# keys:
#   chrome_url <version> <platform> <chrome|driver> [<position>]
#                                                     LINUX_X64, MACOS_ARM64, MACOS_X64,
#                                                     WINDOWS_X64
#                       With a position (the commit position of a Chromium
#                       snapshot build, for a Chrome older than Chrome for
#                       Testing's 115) the address is the snapshot storage's,
#                       for the platform; unsupported platforms return 1.
#   firefox_url <version> <platform>                  LINUX_X64, MACOS, WINDOWS_X64
#   geckodriver_url <version> <platform>              LINUX_X64, MACOS_ARM64, WINDOWS_X64

chrome_url() {
  local version="$1" platform="$2" what="$3" position="${4:-}" dir
  if [ -n "$position" ]; then
    local snapshots archive
    case "$platform" in
      LINUX_X64) snapshots="https://storage.googleapis.com/chromium-browser-snapshots/Linux_x64/$position"; archive=linux ;;
      MACOS_ARM64) snapshots="https://storage.googleapis.com/chromium-browser-snapshots/Mac_Arm/$position"; archive=mac ;;
      MACOS_X64) snapshots="https://storage.googleapis.com/chromium-browser-snapshots/Mac/$position"; archive=mac ;;
      WINDOWS_X64) snapshots="https://storage.googleapis.com/chromium-browser-snapshots/Win_x64/$position"; archive=win ;;
      *) return 1 ;;
    esac
    case "$what" in
      chrome) echo "$snapshots/chrome-$archive.zip" ;;
      driver)
        case "$archive" in
          linux) echo "$snapshots/chromedriver_linux64.zip" ;;
          mac) echo "$snapshots/chromedriver_mac64.zip" ;;
          win) echo "$snapshots/chromedriver_win32.zip" ;;
        esac ;;
      *) return 1 ;;
    esac
    return 0  # passes: the address was printed
  fi
  case "$platform" in
    LINUX_X64)   dir=linux64 ;;
    MACOS_ARM64) dir=mac-arm64 ;;
    MACOS_X64)   dir=mac-x64 ;;
    WINDOWS_X64) dir=win64 ;;
    *) return 1 ;;
  esac
  case "$what" in
    chrome) echo "https://storage.googleapis.com/chrome-for-testing-public/$version/$dir/chrome-$dir.zip" ;;
    driver) echo "https://storage.googleapis.com/chrome-for-testing-public/$version/$dir/chromedriver-$dir.zip" ;;
    *) return 1 ;;
  esac
}

# The Linux archive is .tar.bz2 for a major version below 135 and .tar.xz from
# 135 on: read in each release's SHA256SUMS on archive.mozilla.org (126.0 and
# 134.0 list firefox-<v>.tar.bz2, 135.0 lists firefox-<v>.tar.xz).
firefox_url() {
  local version="$1" platform="$2" site="https://archive.mozilla.org/pub/firefox/releases" ext=tar.xz
  if [ "${version%%.*}" -lt 135 ]; then ext=tar.bz2; fi
  case "$platform" in
    LINUX_X64)   echo "$site/$version/linux-x86_64/en-US/firefox-$version.$ext" ;;
    MACOS)       echo "$site/$version/mac/en-US/Firefox%20$version.dmg" ;;
    WINDOWS_X64) echo "$site/$version/win64/en-US/Firefox%20Setup%20$version.exe" ;;
    *) return 1 ;;
  esac
}

geckodriver_url() {
  local version="$1" platform="$2" site="https://github.com/mozilla/geckodriver/releases/download"
  case "$platform" in
    LINUX_X64)   echo "$site/v$version/geckodriver-v$version-linux64.tar.gz" ;;
    MACOS_ARM64) echo "$site/v$version/geckodriver-v$version-macos-aarch64.tar.gz" ;;
    WINDOWS_X64) echo "$site/v$version/geckodriver-v$version-win64.zip" ;;
    *) return 1 ;;
  esac
}
