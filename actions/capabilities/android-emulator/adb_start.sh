#!/usr/bin/env bash
# Starts the adb server of the SDK's platform-tools and lists its devices.
# Env: ANDROID_HOME. Exits with the status of the first adb call that fails.
set -eo pipefail

"$ANDROID_HOME/platform-tools/adb" start-server
"$ANDROID_HOME/platform-tools/adb" devices
