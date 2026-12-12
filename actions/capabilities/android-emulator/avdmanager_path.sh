#!/usr/bin/env bash
# Prints the path of the avdmanager of the Command-line Tools version tool/versions.env pins, installing that version first when it is missing.
#
# Why a pinned version and not the first avdmanager the runner has: an API
# level written as Major.Minor (37.0, 36.1) is misread by Command-line Tools
# before 22.0, which write `target=android-0` into the AVD. On a hosted
# ubuntu-24.04 runner (tools 12.0) such a phone on the 37.0 google_apis image
# settled and then lost its package service in a loop: surfaceflinger aborted
# in RegionSampling ("Assertion failed:
# !rcEnc->featureInfo()->hasReadColorBufferDma"), measured on this repository's
# rows and in actions/runner-images issue 14484, where tools 22.0 wrote
# `target=android-37.0` and the crash did not come.
#
# The version is ANDROID_CMDLINE_TOOLS_VERSION of tool/versions.env; sdkmanager
# installs `cmdline-tools;<version>` into cmdline-tools/<version>, and checks
# the archive against the checksum of Google's own repository index.
#
# Env: ANDROID_HOME. Argument: `bat` on Windows, where the launchers are
# bin/avdmanager.bat and bin/sdkmanager.bat.
# Exits 1 with an error line when no sdkmanager is found or the pinned
# avdmanager is still missing after the install.
#
# Usage: avdmanager_path.sh [bat]
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../.." && pwd)"
# shellcheck source=/dev/null  # runtime path; not followed at lint time
source "$root/tool/versions.env"

ext=""
if [ "${1:-}" = bat ]; then ext=".bat"; fi
sdk="${ANDROID_HOME:?ANDROID_HOME is not set}"
if command -v cygpath > /dev/null 2>&1; then sdk="$(cygpath "$sdk")"; fi
version="${ANDROID_CMDLINE_TOOLS_VERSION:?tool/versions.env pins no ANDROID_CMDLINE_TOOLS_VERSION}"
avdmanager="$sdk/cmdline-tools/$version/bin/avdmanager$ext"

if [ ! -f "$avdmanager" ]; then
  # The launcher lives at cmdline-tools/<version>/bin/sdkmanager; match the
  # bin/ path, never the name (lib/sdkmanager-classpath.jar matches a name glob).
  sdkmanager="$(find "$sdk/cmdline-tools" -path "*/bin/sdkmanager$ext" -type f | sed -n 1p)"
  [ -n "$sdkmanager" ] || { echo "::error::android-emulator: no sdkmanager under $sdk/cmdline-tools to install Command-line Tools $version" >&2; exit 1; }
  yes | "$sdkmanager" --licenses > /dev/null 2>&1 || true
  "$sdkmanager" "cmdline-tools;$version" > /dev/null
fi
[ -f "$avdmanager" ] || { echo "::error::android-emulator: Command-line Tools $version gave no $avdmanager" >&2; exit 1; }
echo "$avdmanager"
