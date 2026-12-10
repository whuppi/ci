#!/usr/bin/env bash
# Refuses a row that asks for the machine and for something that cannot work
# inside it yet. Run by actions/setup before any capability.
#
# Input by environment: RUNNER_OS and RUNNER_ARCH (the runner's own), and one
# variable per row key that cannot work in the machine, named ROW_ and the key
# in upper case with _ for - (ROW_JAVA, ROW_CHROME, ROW_HEADLESS_DISPLAY,
# ROW_ANDROID_EMULATOR, ROW_IOS_SIMULATOR and so on for each key of the list
# below). A key counts as set when its value is anything but
# empty or false. Exit 1, naming every key that is set in one message, or when
# the runner is not Linux X64.
#
# Usage: check_row_for_vm.sh
set -euo pipefail

if [ "${RUNNER_OS:-}" != Linux ] || [ "${RUNNER_ARCH:-}" != X64 ]; then
  echo "::error::linux-vm: the machine runs on a Linux X64 runner only, this one is ${RUNNER_OS:-unknown} ${RUNNER_ARCH:-unknown}" >&2
  exit 1
fi

bad=""
for key in java chrome firefox safari headless-display hw-accel android-emulator ios-simulator fat-volume rust prebuilt gradle-cache xcode-cache pods-cache; do
  var="ROW_$(printf '%s' "$key" | tr 'a-z-' 'A-Z_')"
  value="${!var:-}"
  case "$value" in
    "" | false) ;;
    *) bad="$bad $key" ;;
  esac
done

if [ -n "$bad" ]; then
  echo "::error::linux-vm: these keys do not work inside the machine yet:$bad" >&2
  exit 1
fi
