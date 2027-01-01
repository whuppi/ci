#!/usr/bin/env bash
# Refuses a row, or a call of the android-emulator capability, whose `android-accel`
# cannot be served, before any download.
#
# `android-accel: none` boots the phone with no accelerator (-accel off), by the Mac
# itself: on a hosted Intel Mac, or inside the x64 macOS machine, which the x86_64
# image needs. It is what a Mac does that has no hypervisor for the phone, and not
# what a developer's Mac does.
#
# Input by environment: ROW_ANDROID_ACCEL (empty or none), ROW_ANDROID_EMULATOR,
# ROW_MACOS_VM (x64, arm64 or empty), RUNNER_OS, RUNNER_ARCH.
#
# Usage: check_android_accel.sh
set -euo pipefail

die() {
  echo "::error::android-emulator: $*" >&2
  exit 1
}

accel="${ROW_ANDROID_ACCEL:-}"
[ -n "$accel" ] || exit 0  # passes: the row takes the accelerator the system gives
[ "$accel" = none ] || die "android-accel is empty or 'none', got '$accel'"
[ "${ROW_ANDROID_EMULATOR:-}" = true ] || die "android-accel needs android-emulator: true, which the row has not"
case "${ROW_MACOS_VM:-}" in
  x64) exit 0 ;;  # passes: the phone boots inside the x64 machine
  "") ;;
  *) die "android-accel: none needs an x64 Mac for the x86_64 image, and the row's machine is ${ROW_MACOS_VM}" ;;
esac
if [ "${RUNNER_OS:-}" != macOS ] || [ "${RUNNER_ARCH:-}" != X64 ]; then
  die "android-accel: none boots the phone by the Mac itself, on an Intel Mac or in the x64 machine; this is ${RUNNER_OS:-unknown} ${RUNNER_ARCH:-unknown}"
fi
