#!/usr/bin/env bash
# Starts the adb server of the SDK's platform-tools and lists its devices.
# Env: ANDROID_HOME. Exits with the status of the first adb call that fails.
set -eo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/android_emulator_limits.sh"
source "$here/../../../tool/ci/capability_lib.sh"
source "$here/phone_user.sh"
export BOUNDED_SUBJECT=android-emulator

# With PHONE_USER the server is that user's (phone_user.sh).
bounded "$ANDROID_EMULATOR_ADB_LIMIT" ${PHONE_USER:+as_phone} "$ANDROID_HOME/platform-tools/adb" start-server
bounded "$ANDROID_EMULATOR_ADB_LIMIT" "$ANDROID_HOME/platform-tools/adb" devices
