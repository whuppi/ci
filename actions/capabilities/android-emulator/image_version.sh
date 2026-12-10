#!/usr/bin/env bash
# Reads the runner image's version and the Android SDK root, for the SDK cache
# of the android-emulator capability.
#
# ImageVersion is a runner PROCESS variable (not in the `env` context), so it
# is read here; an empty value would freeze the key across image updates, the
# exact staleness the key exists to prevent. ANDROID_HOME is the same kind of
# variable: `${{ env.ANDROID_HOME }}` is EMPTY inside a composite action, so the
# root is read here, once, as a POSIX path (cygpath on Windows), and every path
# of the cache is built from it.
#
# Env: ImageVersion, ANDROID_HOME. Exits 1 with an error line when either is empty.
# Result lines, appended to the file the override names:
#   version=<the image's version>
#   sdk=<the SDK root, as a POSIX path>
#
# Override for the offline test (image_version_test.sh); its default is what a
# runner uses, so nothing changes when it is unset:
#   RESULT   the file the result lines are appended to (default GITHUB_OUTPUT)
set -eo pipefail

v="${ImageVersion:-}"
[ -n "$v" ] || { echo "::error::ImageVersion is empty on this runner; the SDK cache key cannot roll with image updates"; exit 1; }
sdk="${ANDROID_HOME:-}"
[ -n "$sdk" ] || { echo "::error::ANDROID_HOME is empty on this runner; the SDK cache has no paths to archive"; exit 1; }
if command -v cygpath &>/dev/null; then sdk="$(cygpath "$sdk")"; fi
{ echo "version=$v"; echo "sdk=$sdk"; } >> "${RESULT:-$GITHUB_OUTPUT}"
