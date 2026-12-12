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
# Result lines, appended to the file RESULT_FILE names (the emulator's own
# version is a result of emulator_version.sh, so this one is named for the image):
#   runner-image=<the image's version>
#   sdk=<the SDK root, as a POSIX path>
set -eo pipefail

here="$(cd "${0%/*}" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"

v="${ImageVersion:-}"
[ -n "$v" ] || { echo "::error::android-emulator: ImageVersion is empty on this runner; the SDK cache key cannot roll with image updates" >&2; exit 1; }
sdk="${ANDROID_HOME:-}"
[ -n "$sdk" ] || { echo "::error::android-emulator: ANDROID_HOME is empty on this runner; the SDK cache has no paths to archive" >&2; exit 1; }
if command -v cygpath &>/dev/null; then sdk="$(cygpath "$sdk")"; fi
write_result runner-image "$v"
write_result sdk "$sdk"
